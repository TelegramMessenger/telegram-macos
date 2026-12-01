import Localization
import Cocoa
import TGUIKit
import NeuralActivityUI
import SwiftSignalKit
import TelegramTheme
import GeneralRows
import TelegramCore
import TelegramUtils
import AvatarUI
import LocalAgent
import InlineStickerLayer

struct AIAssistantSidebarRow: Equatable {
    enum Style: Equatable {
        case normal
        case accent
        case muted
    }

    var title: String
    var symbol: String
    var detail: String? = nil
    var style: Style = .normal
    var selected: Bool = false
    var indent: CGFloat = 0
    var accessory: String? = nil
    var trailing: String? = nil
    var unread: Int = 0
    var removable: Bool = false
    var peer: PeerEquatable? = nil
    var avatar: LocalAgentAvatar? = nil
    var busy: Bool = false
}

private final class AIAssistantSidebarChevronView: View {
    private let glyph = CALayer()
    private var expanded: Bool?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEventLess = true
        layer?.masksToBounds = false
        glyph.contentsGravity = .center
        layer?.addSublayer(glyph)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(image: CGImage?, expanded: Bool, animated: Bool) {
        let previous = self.expanded
        self.expanded = expanded
        isHidden = image == nil
        let size = image?.backingSize ?? .zero
        let side = max(size.width, size.height)
        setFrameSize(NSMakeSize(side, side))
        let angle = expanded ? Double.pi / 2 : 0
        let current = (glyph.presentation()?.value(forKeyPath: "transform.rotation.z") as? NSNumber)?.doubleValue ?? (glyph.value(forKeyPath: "transform.rotation.z") as? NSNumber)?.doubleValue ?? 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glyph.contents = image
        glyph.contentsScale = System.backingScale
        glyph.bounds = CGRect(origin: .zero, size: size)
        glyph.position = CGPoint(x: bounds.midX, y: bounds.midY)
        glyph.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        if animated, previous != nil, previous != expanded, image != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            glyph.animate(from: NSNumber(value: current), to: NSNumber(value: angle), keyPath: "transform.rotation.z", timingFunction: .easeOut, duration: TableView.rowContentDuration)
        } else if previous != expanded || !animated || image == nil {
            glyph.removeAnimation(forKey: "transform.rotation.z")
        }
        CATransaction.commit()
    }
}

final class AIAssistantSidebarRowItem: TableRowItem {
    static let iconSlot: CGFloat = 20
    let row: AIAssistantSidebarRow
    let action: () -> Void
    let menu: (() -> [ContextMenuItem])?
    let remove: (() -> Void)?
    let removeIcon: CGImage?
    let trailing: (() -> Void)?
    let trailingIcon: CGImage?
    let titleLayout: TextViewLayout
    let detailLayout: TextViewLayout?
    let icon: CGImage?
    let accessory: CGImage?
    let unreadLayout: TextViewLayout?
    let account: Account?
    private let _stableId: AnyHashable

    override var stableId: AnyHashable {
        return _stableId
    }

    init(_ initialSize: NSSize, stableId: AnyHashable, row: AIAssistantSidebarRow, account: Account? = nil, action: @escaping () -> Void, menu: (() -> [ContextMenuItem])? = nil, remove: (() -> Void)? = nil, trailing: (() -> Void)? = nil) {
        self._stableId = stableId
        self.row = row
        self.account = account
        self.action = action
        self.menu = menu
        self.remove = row.removable ? remove : nil
        self.removeIcon = row.removable && remove != nil ? AIAssistantChats.symbol("xmark.circle.fill", color: theme.colors.grayIcon, size: 14) : nil
        self.trailing = row.trailing != nil ? trailing : nil
        self.trailingIcon = trailing != nil ? row.trailing.flatMap { AIAssistantChats.symbol($0, color: theme.colors.grayIcon, size: 13) } : nil
        let color: NSColor
        switch row.style {
        case .normal:
            color = theme.colors.text
        case .accent:
            color = theme.colors.accent
        case .muted:
            color = theme.colors.grayText
        }
        let font: NSFont = row.selected || row.unread > 0 ? .medium(.text) : .normal(.text)
        self.unreadLayout = row.unread > 0 ? TextViewLayout(.initialize(string: row.unread > 99 ? "99+" : "\(row.unread)", color: theme.colors.underSelectedColor, font: .medium(.small)), maximumNumberOfLines: 1) : nil
        self.titleLayout = TextViewLayout(.initialize(string: row.title, color: color, font: font), maximumNumberOfLines: 1, truncationType: .end)
        self.detailLayout = row.detail.map { TextViewLayout(.initialize(string: $0, color: theme.colors.grayText, font: .normal(.small)), maximumNumberOfLines: 1) }
        let iconColor = row.style == .accent ? theme.colors.accent : (row.selected ? theme.colors.text : theme.colors.grayIcon)
        let icon = AIAssistantChats.symbol(row.symbol, color: iconColor, size: 14)
        let iconWidth = icon.map { CGFloat($0.width) / System.backingScale } ?? 0
        self.icon = iconWidth > AIAssistantSidebarRowItem.iconSlot ? AIAssistantChats.symbol(row.symbol, color: iconColor, size: floor(14 * AIAssistantSidebarRowItem.iconSlot / iconWidth)) : icon
        self.accessory = row.accessory.flatMap { _ in AIAssistantChats.symbol("chevron.right", color: theme.colors.grayIcon, size: 10) }
        super.init(initialSize)
        _ = makeSize(initialSize.width)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        detailLayout?.measure(width: 90)
        unreadLayout?.measure(width: 40)
        var detailWidth: CGFloat = accessory != nil ? 20 : 0
        if trailingIcon != nil {
            detailWidth += 28
        }
        if let detailLayout {
            detailWidth = detailLayout.layoutSize.width + 10
        }
        if let unreadLayout {
            detailWidth += max(20, unreadLayout.layoutSize.width + 12) + 6
        }
        if row.busy {
            detailWidth += AIAssistantSidebarRowItem.busySide + 6
        }
        titleLayout.measure(width: max(40, width - 16 - 44 - 12 - detailWidth - row.indent))
        return true
    }

    override var height: CGFloat {
        return 34
    }

    static let busySide: CGFloat = 18

    override func viewClass() -> AnyClass {
        return AIAssistantSidebarRowView.self
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        return .single(menu?() ?? [])
    }

    override var accessibilityLabel: String? {
        return row.title
    }
}

private final class AIAssistantSidebarRowView: TableRowView {
    private let pill = Control()
    private let iconView = ImageView()
    private var avatarView: AvatarControl?
    private let titleView = TextView()
    private let detailView = TextView()
    private let accessoryView = AIAssistantSidebarChevronView(frame: .zero)
    private let unreadView = View()
    private let unreadText = TextView()
    private let removeButton = ImageButton()
    private let trailingButton = ImageButton()
    private var busyView: ChatNeuralActivityView?
    private var avatarSticker: InlineStickerItemLayer?
    private var avatarBackdrop: CALayer?
    private var hoverPlayed = false

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pill.addSubview(accessoryView)
        iconView.isAccessibilityDecorative = true
        trailingButton.autohighlight = false
        trailingButton.scaleOnClick = true
        trailingButton.isHidden = true
        trailingButton.set(handler: { [weak self] _ in
            (self?.item as? AIAssistantSidebarRowItem)?.trailing?()
        }, for: .Click)
        removeButton.autohighlight = false
        removeButton.scaleOnClick = true
        removeButton.isHidden = true
        removeButton.set(handler: { [weak self] _ in
            (self?.item as? AIAssistantSidebarRowItem)?.remove?()
        }, for: .Click)
        pill.addSubview(unreadView)
        unreadView.addSubview(unreadText)
        unreadText.userInteractionEnabled = false
        unreadText.isSelectable = false
        pill.layer?.cornerRadius = 8
        pill.scaleOnClick = true
        addSubview(pill)
        pill.addSubview(iconView)
        pill.addSubview(titleView)
        pill.addSubview(detailView)
        pill.addSubview(removeButton)
        pill.addSubview(trailingButton)
        titleView.userInteractionEnabled = false
        titleView.isSelectable = false
        detailView.userInteractionEnabled = false
        detailView.isSelectable = false
        pill.set(handler: { [weak self] _ in
            (self?.item as? AIAssistantSidebarRowItem)?.action()
        }, for: .Click)
        pill.set(handler: { [weak self] _ in
            self?.updatePill()
            self?.playAvatarIfNeeded()
        }, for: .Hover)
        pill.set(handler: { [weak self] _ in
            self?.updatePill()
            self?.hoverPlayed = false
        }, for: .Normal)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    private func playAvatarIfNeeded() {
        guard !hoverPlayed, avatarSticker == nil, let item = item as? AIAssistantSidebarRowItem, let avatar = item.row.avatar, let account = item.account, let avatarView, let file = AIAgentAvatarPlayback.find(avatar.emoji, in: AIAgentAvatarPlayback.animatedEmojies)?.file._parse() else {
            return
        }
        hoverPlayed = true
        let side = avatarView.frame.width
        let backdrop = CALayer()
        backdrop.frame = avatarView.bounds
        backdrop.cornerRadius = side / 2
        backdrop.masksToBounds = true
        backdrop.contents = AIAgentAvatarArtwork.image(emoji: avatar.emoji, palette: avatar.palette, shape: avatar.shape, size: side * System.backingScale, drawsEmoji: false)
        backdrop.opacity = 0
        let stickerSide = floorToScreenPixels(side * 0.7)
        let layer = InlineStickerItemLayer(account: account, file: file, size: NSMakeSize(stickerSide, stickerSide), playPolicy: .onceEnd, ignorePreview: true)
        layer.superview = avatarView
        layer.frame = NSMakeRect(floorToScreenPixels((side - stickerSide) / 2), floorToScreenPixels((side - stickerSide) / 2), stickerSide, stickerSide)
        layer.opacity = 0
        avatarView.layer?.addSublayer(backdrop)
        avatarView.layer?.addSublayer(layer)
        layer.contentDidUpdate = { [weak self, weak layer, weak backdrop] _ in
            let show = {
                guard let self, let layer, layer.opacity == 0, self.avatarSticker === layer else {
                    return
                }
                backdrop?.opacity = 1
                layer.opacity = 1
            }
            if Thread.isMainThread {
                show()
            } else {
                DispatchQueue.main.async(execute: show)
            }
        }
        layer.triggerOnState = (.finished, { [weak self, weak layer, weak backdrop] _ in
            DispatchQueue.main.async {
                guard let self, let layer, self.avatarSticker === layer else {
                    return
                }
                self.avatarSticker = nil
                self.avatarBackdrop = nil
                layer.removeFromSuperlayer()
                backdrop?.removeFromSuperlayer()
            }
        })
        avatarSticker = layer
        avatarBackdrop = backdrop
        layer.isPlayable = true
    }

    private func stopAvatar() {
        avatarSticker?.removeFromSuperlayer()
        avatarBackdrop?.removeFromSuperlayer()
        avatarSticker = nil
        avatarBackdrop = nil
        hoverPlayed = false
    }

    private func updatePill() {
        guard let item = item as? AIAssistantSidebarRowItem else {
            return
        }
        let hovered = pill.controlState == .Hover || removeButton.controlState == .Hover
        removeButton.isHidden = item.remove == nil || !hovered
        detailView.isHidden = item.detailLayout == nil || !removeButton.isHidden
        if item.row.selected {
            pill.backgroundColor = theme.colors.grayText.withAlphaComponent(hovered ? 0.16 : 0.12)
        } else if hovered {
            pill.backgroundColor = theme.colors.grayText.withAlphaComponent(0.1)
        } else {
            pill.backgroundColor = .clear
        }
    }

    override func set(item: TableRowItem, animated: Bool) {
        let previous = self.item as? AIAssistantSidebarRowItem
        super.set(item: item, animated: animated)
        guard let item = item as? AIAssistantSidebarRowItem else {
            return
        }
        if previous?.stableId != item.stableId || previous?.row.avatar != item.row.avatar {
            stopAvatar()
        }
        iconView.image = item.icon
        iconView.sizeToFit()
        pill.setAccessibilityLabel(item.row.title)
        if let peer = item.row.peer, let account = item.account {
            let avatar: AvatarControl
            if let current = avatarView {
                avatar = current
            } else {
                avatar = AvatarControl(font: .avatar(8))
                avatar.setFrameSize(NSMakeSize(18, 18))
                avatar.userInteractionEnabled = false
                pill.addSubview(avatar)
                avatarView = avatar
            }
            avatar.setPeer(account: account, peer: peer.peer, disableForum: true)
            iconView.isHidden = true
        } else {
            avatarView?.removeFromSuperview()
            avatarView = nil
            iconView.isHidden = false
        }
        titleView.update(item.titleLayout)
        detailView.update(item.detailLayout)
        detailView.isHidden = item.detailLayout == nil
        accessoryView.update(image: item.accessory, expanded: item.row.accessory == "chevron.down", animated: animated && previous?.stableId == item.stableId)
        if let icon = item.removeIcon {
            removeButton.set(image: icon, for: .Normal)
        }
        removeButton.setFrameSize(NSSize(width: 24, height: 24))
        removeButton.setAccessibilityLabel(strings().aiAssistantSidebarRowsClear)
        if let icon = item.trailingIcon {
            trailingButton.set(image: icon, for: .Normal)
        }
        trailingButton.isHidden = item.trailingIcon == nil
        trailingButton.setFrameSize(NSSize(width: 24, height: 24))
        trailingButton.setAccessibilityLabel(strings().aiAssistantSidebarRowsNewChatIn(item.row.title))
        if item.row.busy {
            if busyView == nil {
                let view = ChatNeuralActivityView(frame: NSMakeRect(0, 0, AIAssistantSidebarRowItem.busySide, AIAssistantSidebarRowItem.busySide))
                view.color = theme.colors.grayText
                pill.addSubview(view)
                busyView = view
                if animated {
                    view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
            }
        } else if let view = busyView {
            busyView = nil
            performSubviewRemoval(view, animated: animated)
        }
        unreadText.update(item.unreadLayout)
        unreadView.isHidden = item.unreadLayout == nil
        if let layout = item.unreadLayout {
            unreadView.setFrameSize(NSSize(width: max(20, layout.layoutSize.width + 12), height: 20))
            unreadView.backgroundColor = theme.colors.accent
            unreadView.layer?.cornerRadius = 10
            unreadText.center()
        }
        updatePill()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        pill.frame = NSMakeRect(8, 1, frame.width - 16, frame.height - 2)
        let indent = (item as? AIAssistantSidebarRowItem)?.row.indent ?? 0
        iconView.setFrameOrigin(NSMakePoint(12 + indent + floor((AIAssistantSidebarRowItem.iconSlot - iconView.frame.width) / 2), floor((pill.frame.height - iconView.frame.height) / 2)))
        avatarView?.setFrameOrigin(NSMakePoint(12 + indent, floor((pill.frame.height - 18) / 2)))
        titleView.setFrameOrigin(NSMakePoint(38 + indent, floor((pill.frame.height - titleView.frame.height) / 2)))
        accessoryView.setFrameOrigin(NSMakePoint(pill.frame.width - accessoryView.frame.width - 14, floor((pill.frame.height - accessoryView.frame.height) / 2)))
        let unreadWidth = unreadView.isHidden ? 0 : unreadView.frame.width + 8
        unreadView.setFrameOrigin(NSMakePoint(pill.frame.width - unreadView.frame.width - 10, floor((pill.frame.height - unreadView.frame.height) / 2)))
        let busyWidth = busyView == nil ? 0 : AIAssistantSidebarRowItem.busySide + 6
        busyView?.setFrameOrigin(NSMakePoint(pill.frame.width - AIAssistantSidebarRowItem.busySide - 10 - unreadWidth, floor((pill.frame.height - AIAssistantSidebarRowItem.busySide) / 2)))
        detailView.setFrameOrigin(NSMakePoint(pill.frame.width - detailView.frame.width - 12 - unreadWidth - busyWidth, floor((pill.frame.height - detailView.frame.height) / 2)))
        removeButton.setFrameOrigin(NSMakePoint(pill.frame.width - removeButton.frame.width - 8, floor((pill.frame.height - removeButton.frame.height) / 2)))
        let accessoryLeft = accessoryView.isHidden ? pill.frame.width - 8 : accessoryView.frame.minX - 6
        trailingButton.setFrameOrigin(NSMakePoint(accessoryLeft - trailingButton.frame.width, floor((pill.frame.height - trailingButton.frame.height) / 2)))
    }
}

final class AIAssistantSidebarSectionItem: TableRowItem {
    let collapsed: Bool
    let toggle: (() -> Void)?
    let actionTitle: String?
    let action: (() -> Void)?
    let titleLayout: TextViewLayout
    let countLayout: TextViewLayout?
    let actionLayout: TextViewLayout?
    let chevron: CGImage?
    let first: Bool
    let drag: ((AIAssistantSidebarDragPhase, NSEvent) -> Void)?
    let menu: (() -> [ContextMenuItem])?
    private let _stableId: AnyHashable

    override var stableId: AnyHashable {
        return _stableId
    }

    init(_ initialSize: NSSize, stableId: AnyHashable, title: String, count: Int?, first: Bool, collapsed: Bool, toggle: (() -> Void)?, actionTitle: String? = nil, action: (() -> Void)? = nil, drag: ((AIAssistantSidebarDragPhase, NSEvent) -> Void)? = nil, menu: (() -> [ContextMenuItem])? = nil) {
        self._stableId = stableId
        self.drag = drag
        self.menu = menu
        self.collapsed = collapsed
        self.toggle = toggle
        self.actionTitle = actionTitle
        self.action = action
        self.first = first
        self.titleLayout = TextViewLayout(.initialize(string: title, color: theme.colors.text, font: .semibold(.text)), maximumNumberOfLines: 1)
        self.countLayout = count.flatMap { $0 > 0 ? TextViewLayout(.initialize(string: "\($0)", color: theme.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 1) : nil }
        self.actionLayout = actionTitle.map { TextViewLayout(.initialize(string: $0, color: theme.colors.accent, font: .normal(.text)), maximumNumberOfLines: 1) }
        self.chevron = toggle == nil ? nil : AIAssistantChats.symbol("chevron.right", color: theme.colors.grayIcon, size: 10)
        super.init(initialSize)
        _ = makeSize(initialSize.width)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        titleLayout.measure(width: width - 140)
        countLayout?.measure(width: 40)
        actionLayout?.measure(width: 80)
        return true
    }

    override var height: CGFloat {
        return first ? 34 : 44
    }

    override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(titleLayout.attributedString)
    }

    override var accessibilityValue: String? {
        return countLayout.map(\.attributedString).map(TGUIKitAccessibility.spokenText)
    }

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        return .single(menu?() ?? [])
    }

    override func viewClass() -> AnyClass {
        return AIAssistantSidebarSectionView.self
    }
}

enum AIAssistantSidebarDragPhase {
    case began
    case moved
    case ended
}

private final class AIAssistantSidebarSectionHeader: Control {
    var onDrag: ((AIAssistantSidebarDragPhase, NSEvent) -> Void)?
    private var start: NSPoint?
    private var dragging = false

    override func mouseDown(with event: NSEvent) {
        start = event.locationInWindow
        dragging = false
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if !dragging, let start, let onDrag, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 {
            dragging = true
            NSCursor.closedHand.push()
            onDrag(.began, event)
        }
        if dragging {
            onDrag?(.moved, event)
        } else {
            super.mouseDragged(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        start = nil
        guard dragging else {
            super.mouseUp(with: event)
            return
        }
        dragging = false
        NSCursor.pop()
        updateState()
        onDrag?(.ended, event)
    }
}

private final class AIAssistantSidebarSectionView: TableRowView {
    private let separator = View()
    private let header = AIAssistantSidebarSectionHeader()
    private let titleView = TextView()
    private let countView = TextView()
    private let chevronView = AIAssistantSidebarChevronView(frame: .zero)
    private let actionButton = Control()
    private let actionText = TextView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(separator)
        addSubview(header)
        header.addSubview(chevronView)
        header.addSubview(titleView)
        header.addSubview(countView)
        addSubview(actionButton)
        actionButton.addSubview(actionText)
        actionButton.scaleOnClick = true
        for view in [titleView, countView, actionText] {
            view.userInteractionEnabled = false
            view.isSelectable = false
        }
        header.set(handler: { [weak self] _ in
            (self?.item as? AIAssistantSidebarSectionItem)?.toggle?()
        }, for: .Click)
        header.onDrag = { [weak self] phase, event in
            (self?.item as? AIAssistantSidebarSectionItem)?.drag?(phase, event)
        }
        actionButton.set(handler: { [weak self] _ in
            (self?.item as? AIAssistantSidebarSectionItem)?.action?()
        }, for: .Click)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func set(item: TableRowItem, animated: Bool) {
        let previous = self.item as? AIAssistantSidebarSectionItem
        super.set(item: item, animated: animated)
        guard let item = item as? AIAssistantSidebarSectionItem else {
            return
        }
        separator.backgroundColor = theme.colors.grayText.withAlphaComponent(0.16)
        separator.isHidden = item.first
        titleView.update(item.titleLayout)
        countView.update(item.countLayout)
        countView.isHidden = item.countLayout == nil
        chevronView.update(image: item.chevron, expanded: !item.collapsed, animated: animated && previous?.stableId == item.stableId)
        actionText.update(item.actionLayout)
        actionButton.isHidden = item.actionLayout == nil
        actionButton.setAccessibilityLabel(item.actionTitle)
        header.setAccessibilityLabel(TGUIKitAccessibility.spokenText(item.titleLayout.attributedString))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        separator.frame = NSMakeRect(20, 6, frame.width - 40, .borderSize)
        let top: CGFloat = (item as? AIAssistantSidebarSectionItem)?.first == true ? 0 : 10
        let height = frame.height - top
        header.frame = NSMakeRect(8, top, frame.width - 100, height)
        titleView.setFrameOrigin(NSMakePoint(14, floor((height - titleView.frame.height) / 2)))
        countView.setFrameOrigin(NSMakePoint(titleView.frame.maxX + 6, floor((height - countView.frame.height) / 2)))
        let chevronX = (countView.isHidden ? titleView.frame.maxX : countView.frame.maxX) + 6
        chevronView.setFrameOrigin(NSMakePoint(chevronX, floor((height - chevronView.frame.height) / 2)))
        actionButton.frame = NSMakeRect(frame.width - actionText.frame.width - 30, top, actionText.frame.width + 10, height)
        actionText.setFrameOrigin(NSMakePoint(5, floor((height - actionText.frame.height) / 2)))
    }
}

final class AIAssistantSidebarTextItem: TableRowItem {
    enum Kind {
        case header
        case note
        case gap
    }

    let kind: Kind
    let layout: TextViewLayout?
    private let _stableId: AnyHashable

    override var stableId: AnyHashable {
        return _stableId
    }

    init(_ initialSize: NSSize, stableId: AnyHashable, kind: Kind, text: String = "") {
        self._stableId = stableId
        self.kind = kind
        switch kind {
        case .header:
            self.layout = TextViewLayout(.initialize(string: text, color: theme.colors.grayText, font: .medium(.short)), maximumNumberOfLines: 1)
        case .note:
            self.layout = TextViewLayout(.initialize(string: text, color: theme.colors.grayText, font: .normal(.small)))
        case .gap:
            self.layout = nil
        }
        super.init(initialSize)
        _ = makeSize(initialSize.width)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        layout?.measure(width: width - 44)
        return true
    }

    override var height: CGFloat {
        switch kind {
        case .header:
            return 30
        case .note:
            return (layout?.layoutSize.height ?? 0) + 10
        case .gap:
            return 8
        }
    }

    override var accessibilityLabel: String? {
        guard let text = layout.map(\.attributedString).map(TGUIKitAccessibility.spokenText), !text.isEmpty else {
            return nil
        }
        return text
    }

    override var accessibilityIsSpacer: Bool {
        return kind == .gap
    }

    override func viewClass() -> AnyClass {
        return AIAssistantSidebarTextView.self
    }
}

private final class AIAssistantSidebarTextView: TableRowView {
    private let textView = TextView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        textView.userInteractionEnabled = false
        textView.isSelectable = false
        addSubview(textView)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        textView.update((item as? AIAssistantSidebarTextItem)?.layout)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? AIAssistantSidebarTextItem else {
            return
        }
        switch item.kind {
        case .header:
            textView.setFrameOrigin(NSMakePoint(22, frame.height - textView.frame.height - 6))
        case .note, .gap:
            textView.setFrameOrigin(NSMakePoint(22, 4))
        }
    }
}

final class AIAssistantSidebarSearchItem: SearchRowItem {
    override func viewClass() -> AnyClass {
        return AIAssistantSidebarSearchView.self
    }

    override var height: CGFloat {
        return 44
    }
}

private final class AIAssistantSidebarSearchView: SearchRowView {
    override var backdorColor: NSColor {
        return .clear
    }

    override func updateColors() {
        super.updateColors()
        backgroundColor = .clear
        containerView.backgroundColor = .clear
        searchView.backgroundColor = theme.colors.grayText.withAlphaComponent(0.14)
    }

    override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        searchView.backgroundColor = theme.colors.grayText.withAlphaComponent(0.14)
    }
}

final class AIAssistantTemplateRowItem: TableRowItem {
    let template: AIAssistantAgentTemplate
    let action: () -> Void
    let titleLayout: TextViewLayout
    let summaryLayout: TextViewLayout
    let icon: CGImage?
    private let _stableId: AnyHashable

    override var stableId: AnyHashable {
        return _stableId
    }

    init(_ initialSize: NSSize, stableId: AnyHashable, template: AIAssistantAgentTemplate, action: @escaping () -> Void) {
        self._stableId = stableId
        self.template = template
        self.action = action
        self.titleLayout = TextViewLayout(.initialize(string: template.title, color: theme.colors.text, font: .medium(.title)), maximumNumberOfLines: 1)
        self.summaryLayout = TextViewLayout(.initialize(string: template.summary, color: theme.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 2)
        self.icon = AIAssistantChats.symbol(template.symbol, color: .white, size: 19)
        super.init(initialSize)
        _ = makeSize(initialSize.width)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        let textWidth = width - 40 - 16 - 44 - 12 - 30
        titleLayout.measure(width: textWidth)
        summaryLayout.measure(width: textWidth)
        return true
    }

    override var height: CGFloat {
        return max(64, 14 + titleLayout.layoutSize.height + 2 + summaryLayout.layoutSize.height + 14) + 10
    }

    override var accessibilityLabel: String? {
        return template.title
    }

    override var accessibilityValue: String? {
        return template.summary
    }

    override func viewClass() -> AnyClass {
        return AIAssistantTemplateRowView.self
    }
}

private final class AIAssistantTemplateRowView: TableRowView {
    private let card = Control()
    private let tile = View()
    private let gradient = CAGradientLayer()
    private let iconView = ImageView()
    private let titleView = TextView()
    private let summaryView = TextView()
    private let chevron = ImageView()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(card)
        card.layer?.cornerRadius = 14
        card.scaleOnClick = true
        tile.layer?.cornerRadius = 11
        tile.layer?.masksToBounds = true
        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
        tile.layer?.addSublayer(gradient)
        tile.addSubview(iconView)
        iconView.isAccessibilityDecorative = true
        chevron.isAccessibilityDecorative = true
        card.addSubview(tile)
        card.addSubview(titleView)
        card.addSubview(summaryView)
        card.addSubview(chevron)
        for view in [titleView, summaryView] {
            view.userInteractionEnabled = false
            view.isSelectable = false
        }
        card.set(handler: { [weak self] _ in
            (self?.item as? AIAssistantTemplateRowItem)?.action()
        }, for: .Click)
        card.set(handler: { [weak self] _ in
            self?.updateCard()
        }, for: .Hover)
        card.set(handler: { [weak self] _ in
            self?.updateCard()
        }, for: .Normal)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return .clear
    }

    private func updateCard() {
        let base = theme.colors.background
        card.backgroundColor = card.controlState == .Hover ? base.blended(withFraction: 0.06, of: theme.colors.text) ?? base : base
    }

    override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        guard let item = item as? AIAssistantTemplateRowItem else {
            return
        }
        gradient.colors = item.template.colors.map(\.cgColor)
        iconView.image = item.icon
        iconView.sizeToFit()
        titleView.update(item.titleLayout)
        summaryView.update(item.summaryLayout)
        chevron.image = theme.icons.generalNext
        chevron.sizeToFit()
        card.setAccessibilityLabel(item.template.title)
        updateCard()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        card.frame = NSMakeRect(20, 5, frame.width - 40, frame.height - 10)
        tile.frame = NSMakeRect(14, floor((card.frame.height - 40) / 2), 40, 40)
        gradient.frame = tile.bounds
        iconView.center()
        let textHeight = titleView.frame.height + 2 + summaryView.frame.height
        let top = floor((card.frame.height - textHeight) / 2)
        titleView.setFrameOrigin(NSMakePoint(tile.frame.maxX + 12, top))
        summaryView.setFrameOrigin(NSMakePoint(tile.frame.maxX + 12, top + titleView.frame.height + 2))
        chevron.setFrameOrigin(NSMakePoint(card.frame.width - chevron.frame.width - 14, floor((card.frame.height - chevron.frame.height) / 2)))
    }
}
