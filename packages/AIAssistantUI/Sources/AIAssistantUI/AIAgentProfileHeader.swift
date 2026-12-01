import Cocoa
import TGUIKit
import TelegramCore
import TelegramContext
import TelegramTheme
import GeneralRows
import LocalAgent
import InlineStickerLayer
import TelegramMedia
import DiceCache
import SwiftSignalKit

final class AIAgentAvatarPlayback {
    var file: TelegramMediaFile?
    var played = false
    static var animatedEmojies: [String: StickerPackItem] = [:]

    static func normalized(_ emoji: String) -> String {
        return String(String.UnicodeScalarView(emoji.unicodeScalars.filter { $0.value != 0xFE0F && $0.value != 0xFE0E }))
    }

    static func find(_ emoji: String, in stickers: [String: StickerPackItem]) -> StickerPackItem? {
        if let item = stickers[emoji] {
            return item
        }
        let key = normalized(emoji)
        if let item = stickers[key] {
            return item
        }
        return stickers.first(where: { normalized($0.key) == key })?.value
    }

    static func resolve(_ emojis: Set<String>, diceCache: DiceCache) -> Signal<[String: StickerPackItem], NoError> {
        return diceCache.animatedEmojiIndex
        |> filter { !$0.isEmpty }
        |> take(1)
        |> mapToSignal { index -> Signal<[String: StickerPackItem], NoError> in
            var keys: [String: String] = [:]
            for emoji in emojis {
                if let key = matchingKey(emoji, in: index.keys) {
                    keys[emoji] = key
                }
            }
            if keys.isEmpty {
                return .single([:])
            }
            return diceCache.animatedEmojies(for: Set(keys.values), in: index)
            |> map { items -> [String: StickerPackItem] in
                var result: [String: StickerPackItem] = [:]
                for (emoji, key) in keys {
                    if let item = items[key] {
                        result[emoji] = item
                    }
                }
                return result
            }
        }
    }

    private static func matchingKey(_ emoji: String, in keys: Set<String>) -> String? {
        if keys.contains(emoji) {
            return emoji
        }
        let key = normalized(emoji)
        if keys.contains(key) {
            return key
        }
        return keys.first(where: { normalized($0) == key })
    }
}

struct AIProfileHeaderAction {
    let title: String
    let symbol: String
    let destructive: Bool
    let handler: (NSView) -> Void

    init(title: String, symbol: String, destructive: Bool = false, handler: @escaping (NSView) -> Void) {
        self.title = title
        self.symbol = symbol
        self.destructive = destructive
        self.handler = handler
    }
}

final class AIAgentProfileHeaderItem: GeneralRowItem {
    struct Content: Equatable {
        let name: String
        let role: String
        let avatar: LocalAgentAvatar
        let animation: Int64?
    }

    static let avatarSide: CGFloat = 96
    static let actionHeight: CGFloat = 58

    let context: any AccountContextProtocol
    let content: Content
    let playback: AIAgentAvatarPlayback?
    let actions: [AIProfileHeaderAction]
    let nameLayout: TextViewLayout
    let roleLayout: TextViewLayout?
    let image: CGImage?

    init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, content: Content, playback: AIAgentAvatarPlayback?, actions: [AIProfileHeaderAction]) {
        self.context = context
        self.content = content
        self.playback = playback
        self.actions = actions
        self.nameLayout = TextViewLayout(.initialize(string: content.name, color: theme.colors.text, font: .medium(18)), maximumNumberOfLines: 2, alignment: .center)
        self.roleLayout = content.role.isEmpty ? nil : TextViewLayout(.initialize(string: content.role, color: theme.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 3, alignment: .center)
        self.image = AIAgentAvatarArtwork.image(emoji: content.avatar.emoji, palette: content.avatar.palette, shape: content.avatar.shape, size: AIAgentProfileHeaderItem.avatarSide * System.backingScale)
        super.init(initialSize, stableId: stableId, viewType: .legacy)
    }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
        _ = super.makeSize(width, oldWidth: oldWidth)
        nameLayout.measure(width: width - 60)
        roleLayout?.measure(width: width - 60)
        return true
    }

    override var height: CGFloat {
        var height: CGFloat = 8 + AIAgentProfileHeaderItem.avatarSide + 12 + nameLayout.layoutSize.height
        if let roleLayout {
            height += 4 + roleLayout.layoutSize.height
        }
        if !actions.isEmpty {
            height += 16 + AIAgentProfileHeaderItem.actionHeight
        }
        return height + 4
    }

    override func viewClass() -> AnyClass {
        return AIAgentProfileHeaderView.self
    }

    override var accessibilityLabel: String? {
        return [content.name, content.role].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

private final class AIProfileActionButton: Control {
    private let icon = ImageView()
    private let label = TextView()
    var handler: ((NSView) -> Void)?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.cornerRadius = 12
        scaleOnClick = true
        addSubview(icon)
        addSubview(label)
        label.userInteractionEnabled = false
        label.isSelectable = false
        icon.isEventLess = true
        icon.isAccessibilityDecorative = true
        set(handler: { [weak self] control in
            self?.handler?(control)
        }, for: .Click)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(_ action: AIProfileHeaderAction, width: CGFloat) {
        let color = action.destructive ? theme.colors.redUI : theme.colors.accent
        backgroundColor = theme.colors.background
        icon.image = AIAssistantChats.symbol(action.symbol, color: color, size: 18)
        icon.sizeToFit()
        let layout = TextViewLayout(.initialize(string: action.title, color: color, font: .normal(12)), maximumNumberOfLines: 1, alignment: .center)
        layout.measure(width: width - 8)
        label.update(layout)
        handler = action.handler
        setAccessibilityLabel(action.title)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let box: CGFloat = 22
        let total = box + 4 + label.frame.height
        let top = floorToScreenPixels((frame.height - total) / 2)
        icon.setFrameOrigin(NSMakePoint(floorToScreenPixels((frame.width - icon.frame.width) / 2), top + floorToScreenPixels((box - icon.frame.height) / 2)))
        label.setFrameOrigin(NSMakePoint(floorToScreenPixels((frame.width - label.frame.width) / 2), top + box + 4))
    }
}

private final class AIAgentProfileHeaderView: GeneralContainableRowView {
    private let avatar = View(frame: NSMakeRect(0, 0, AIAgentProfileHeaderItem.avatarSide, AIAgentProfileHeaderItem.avatarSide))
    private let nameView = TextView()
    private let roleView = TextView()
    private var buttons: [AIProfileActionButton] = []
    private var sticker: InlineStickerItemLayer?
    private var stickerAvatar: LocalAgentAvatar?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        avatar.layer?.cornerRadius = AIAgentProfileHeaderItem.avatarSide / 2
        avatar.layer?.masksToBounds = true
        addSubview(avatar)
        addSubview(nameView)
        addSubview(roleView)
        nameView.isSelectable = false
        roleView.isSelectable = false
        nameView.userInteractionEnabled = false
        roleView.userInteractionEnabled = false
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var backdorColor: NSColor {
        return theme.colors.listBackground
    }

    override func updateColors() {
        super.updateColors()
        nameView.backgroundColor = backdorColor
        roleView.backgroundColor = backdorColor
    }

    private var actionWidth: CGFloat {
        guard let item = item as? AIAgentProfileHeaderItem, !item.actions.isEmpty else {
            return 0
        }
        let spacing: CGFloat = 10
        let available = min(containerView.frame.width - 40, 360)
        return floorToScreenPixels((available - spacing * CGFloat(item.actions.count - 1)) / CGFloat(item.actions.count))
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        guard let item = item as? AIAgentProfileHeaderItem else {
            return
        }
        if let stickerAvatar, stickerAvatar != item.content.avatar {
            sticker?.removeFromSuperlayer()
            sticker = nil
            self.stickerAvatar = nil
        }
        if sticker == nil || sticker?.opacity == 0 {
            avatar.layer?.contents = item.image
        }
        nameView.update(item.nameLayout)
        roleView.update(item.roleLayout)
        roleView.isHidden = item.roleLayout == nil
        while buttons.count > item.actions.count {
            buttons.removeLast().removeFromSuperview()
        }
        while buttons.count < item.actions.count {
            let button = AIProfileActionButton(frame: NSMakeRect(0, 0, 80, AIAgentProfileHeaderItem.actionHeight))
            addSubview(button)
            buttons.append(button)
        }
        let width = actionWidth
        for (button, action) in zip(buttons, item.actions) {
            button.setFrameSize(NSMakeSize(max(width, 60), AIAgentProfileHeaderItem.actionHeight))
            button.update(action, width: max(width, 60))
        }
        needsLayout = true
        playIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        playIfNeeded()
    }

    private func playIfNeeded() {
        guard window != nil, let item = item as? AIAgentProfileHeaderItem, let playback = item.playback, !playback.played, let file = playback.file else {
            return
        }
        playback.played = true
        let avatarValue = item.content.avatar
        let side = floorToScreenPixels(AIAgentProfileHeaderItem.avatarSide * 0.7)
        let layer = InlineStickerItemLayer(account: item.context.account, file: file, size: NSMakeSize(side, side), playPolicy: .onceEnd, ignorePreview: true)
        layer.superview = avatar
        layer.frame = NSMakeRect(floorToScreenPixels((avatar.frame.width - side) / 2), floorToScreenPixels((avatar.frame.height - side) / 2), side, side)
        layer.opacity = 0
        avatar.layer?.addSublayer(layer)
        let background = AIAgentAvatarArtwork.image(emoji: avatarValue.emoji, palette: avatarValue.palette, shape: avatarValue.shape, size: AIAgentProfileHeaderItem.avatarSide * System.backingScale, drawsEmoji: false)
        layer.contentDidUpdate = { [weak self, weak layer] _ in
            let show = {
                guard let self, let layer, layer.opacity == 0, self.sticker === layer else {
                    return
                }
                self.avatar.layer?.contents = background
                layer.opacity = 1
            }
            if Thread.isMainThread {
                show()
            } else {
                DispatchQueue.main.async(execute: show)
            }
        }
        layer.triggerOnState = (.finished, { [weak self, weak layer] _ in
            DispatchQueue.main.async {
                guard let self, let layer, self.sticker === layer else {
                    return
                }
                self.avatar.layer?.contents = (self.item as? AIAgentProfileHeaderItem)?.image
                self.sticker = nil
                self.stickerAvatar = nil
                layer.animateAlpha(from: CGFloat(layer.opacity), to: 0, duration: 0.25, removeOnCompletion: false, completion: { [weak layer] _ in
                    layer?.removeFromSuperlayer()
                })
            }
        })
        sticker = layer
        stickerAvatar = avatarValue
        layer.isPlayable = true
    }

    override func layout() {
        super.layout()
        guard let item = item as? AIAgentProfileHeaderItem else {
            return
        }
        let width = containerView.frame.width
        avatar.setFrameOrigin(NSMakePoint(floorToScreenPixels((width - avatar.frame.width) / 2), 8))
        nameView.setFrameOrigin(NSMakePoint(floorToScreenPixels((width - nameView.frame.width) / 2), avatar.frame.maxY + 12))
        var bottom = nameView.frame.maxY
        if item.roleLayout != nil {
            roleView.setFrameOrigin(NSMakePoint(floorToScreenPixels((width - roleView.frame.width) / 2), nameView.frame.maxY + 4))
            bottom = roleView.frame.maxY
        }
        let buttonWidth = max(actionWidth, 60)
        for (button, action) in zip(buttons, item.actions) where button.frame.width != buttonWidth {
            button.setFrameSize(NSMakeSize(buttonWidth, AIAgentProfileHeaderItem.actionHeight))
            button.update(action, width: buttonWidth)
        }
        let spacing: CGFloat = 10
        let total = buttons.reduce(0) { $0 + $1.frame.width } + spacing * CGFloat(max(0, buttons.count - 1))
        var x = floorToScreenPixels((width - total) / 2)
        for button in buttons {
            button.setFrameOrigin(NSMakePoint(x, bottom + 16))
            x += button.frame.width + spacing
        }
    }
}
