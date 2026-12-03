import Cocoa
import TGUIKit
import TelegramTheme
import TelegramContext
import InlineStickers
import ChatModeTypes
import InlineStickerLayer
import InputView
import InputDataUI
import Localization
import LoomCore
import LoomUI

final class ChatActionChipsEmojiHost: NSView {
    private let sticker: InlineStickerItemLayer

    init(context: any AccountContextProtocol, fileId: Int64, emoji: String, size: CGFloat) {
        sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: TextInputTextCustomEmojiAttribute(fileId: fileId, file: nil, emoji: emoji), size: NSMakeSize(size, size))
        super.init(frame: NSMakeRect(0, 0, size, size))
        wantsLayer = true
        sticker.isPlayable = true
        layer?.addSublayer(sticker)
        sticker.frame = bounds
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()
        sticker.frame = bounds
    }
}

final class ChatActionChipsLoom: NSObject {
    static let height: CGFloat = ChatActionChipsView.height
    static let gap: CGFloat = ChatActionChipsView.gap
    static let fadeDuration = 0.2
    private static let chipHeight: CGFloat = 28
    private static let spacing: CGFloat = 8
    private static let inset: CGFloat = 2
    private static let emojiSize: CGFloat = 16
    private static let emojiGap: CGFloat = 5

    private struct Chip {
        let chip: ChatCustomActionChip
        let size: NSSize
        let text: String
        let textSize: NSSize
        let color: NSColor
        let emoji: Int64?
    }

    let screen: ChatInputPartScreen
    var view: NSView { screen.view }
    var launch: ((ChatTextSendFlightSource) -> Void)?
    var solidTint: NSColor? {
        didSet { push() }
    }
    var groupedGlass = false {
        didSet {
            guard groupedGlass != oldValue else { return }
            push()
        }
    }
    private(set) var chips: [ChatCustomActionChip] = []

    private let context: any AccountContextProtocol
    private let images: ChatLoomImageMap
    private var laid: [Chip] = []
    var flown: Set<String> = []
    private var emojiHosts: [Int64: ChatActionChipsEmojiHost] = [:]
    private var anchors: [String: ChatInputDocumentMenuAnchor] = [:]
    private var size: NSSize = .zero
    private var transition: ContainedViewLayoutTransition = .immediate
    private var last: Value = .null

    init?(context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        self.context = context
        let images = ChatLoomImageMap(prefix: "chatActionChip")
        self.images = images
        var hosts: (() -> [Int64: ChatActionChipsEmojiHost])?
        weak var owner: ChatActionChipsLoom?
        let libraries = ChatInputPartsLoomLibrary.actionChips { owner }
        guard let screen = ChatInputPartScreen(.bundled(id: "chat.input.actionchips", bundle: .module), environment: environment, account: nil, frame: .zero, state: [:], libraries: libraries, images: images, media: { element, _ in
            let name = element.style.image
            guard name.hasPrefix("chatActionChipEmoji:"), let id = Int64(name.dropFirst("chatActionChipEmoji:".count)), let host = hosts?()[id] else { return nil }
            return ChatInputRecordingHostedView(host)
        }), screen.part != nil else { return nil }
        self.screen = screen
        super.init()
        hosts = { [weak self] in self?.emojiHosts ?? [:] }
        screen.role = "actionchips"
        owner = self
    }

    static func frame(field: NSRect) -> NSRect {
        NSMakeRect(field.minX, field.minY - height - gap, field.width, height)
    }

    var contentSize: NSSize {
        let inset = Self.inset * 2
        let gaps = CGFloat(max(0, laid.count - 1)) * Self.spacing
        return NSMakeSize(laid.reduce(inset) { $0 + $1.size.width } + gaps, Self.height)
    }

    var fitsWithoutScrolling: Bool {
        contentSize.width <= size.width
    }

    func obstruction(tableMaxY: CGFloat, in view: NSView) -> CGFloat {
        let rect: NSRect
        if let superview = screen.view.superview, screen.view.frame.size != .zero {
            rect = view.convert(screen.view.frame, from: superview)
        } else if let presenter = screen.presenter, presenter.view.window != nil, let element = presenter.view.element(id: presenter.prefix + "chips.root") {
            rect = view.convert(presenter.view.rect(of: element), from: presenter.view)
        } else {
            return 0
        }
        return max(0, tableMaxY - (view.isFlipped ? rect.minY : rect.maxY))
    }

    var isShown: Bool {
        screen.isAttached || screen.view.superview != nil
    }

    func show(in inputView: ChatInputView, animated: Bool) {
        if let document = inputView.document {
            screen.attach(to: document, role: "actionchips", animated: animated)
        } else {
            inputView.addSubview(screen.view)
            if animated {
                screen.view.wantsLayer = true
                screen.view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        }
    }

    func remove(animated: Bool) {
        if screen.isAttached {
            screen.detach(fade: animated ? Self.fadeDuration : 0)
        } else if animated {
            screen.view.wantsLayer = true
            performSubviewRemoval(screen.view, animated: true)
        } else {
            screen.view.removeFromSuperview()
        }
        for anchor in anchors.values {
            anchor.removeFromSuperview()
        }
        anchors = [:]
    }

    func update(_ chips: [ChatCustomActionChip], animated: Bool) {
        self.chips = chips
        let ids = Set(chips.map(\.id))
        flown = flown.intersection(ids)
        var nextHosts: [Int64: ChatActionChipsEmojiHost] = [:]
        laid = chips.map { chip in
            let emoji = chip.style == .add ? nil : chip.iconFileId
            if let emoji {
                nextHosts[emoji] = emojiHosts[emoji] ?? ChatActionChipsEmojiHost(context: context, fileId: emoji, emoji: chip.icon, size: Self.emojiSize)
            }
            let text: String
            let color: NSColor
            switch chip.style {
            case .add:
                text = ""
                color = theme.colors.text
            case .pinned:
                text = chip.icon.isEmpty || emoji != nil ? chip.title : chip.icon + "  " + chip.title
                color = theme.colors.text
            case .suggested:
                text = chip.icon.isEmpty || emoji != nil ? chip.title : chip.icon + "  " + chip.title
                color = theme.colors.accent
            }
            let layout = TextViewLayout(.initialize(string: text, color: color, font: .medium(.text)), maximumNumberOfLines: 1, truncationType: .end)
            layout.measure(width: 220)
            let emojiWidth = emoji != nil ? Self.emojiSize + Self.emojiGap : 0
            let width = chip.style == .add ? Self.chipHeight : layout.layoutSize.width + 26 + emojiWidth
            return Chip(chip: chip, size: NSMakeSize(width, Self.chipHeight), text: text, textSize: layout.layoutSize, color: color, emoji: emoji)
        }
        emojiHosts = nextHosts
        transition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        push()
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        self.size = size
        self.transition = transition
        push()
    }

    func updateLayout(field: NSRect, transition: ContainedViewLayoutTransition) {
        let frame = Self.frame(field: field)
        transition.updateFrame(view: screen.view, frame: frame)
        updateLayout(size: frame.size, transition: transition)
    }

    func glassSlots() -> [(id: String, frame: NSRect, radius: CGFloat, tint: NSColor?)] {
        var x = Self.inset
        let y = floor((Self.height - Self.chipHeight) / 2)
        var result: [(id: String, frame: NSRect, radius: CGFloat, tint: NSColor?)] = []
        for chip in laid {
            result.append(("glass.chip.\(chip.chip.id)", NSMakeRect(x, y, chip.size.width, chip.size.height), Self.chipHeight / 2, solidTint))
            x += chip.size.width + Self.spacing
        }
        return result
    }

    private func plusName(_ color: NSColor) -> Value {
        let key = "chatActionChip:plus:\(ChatInputAccessoryLoomContent.color(color))"
        if images.images[key] == nil, let image = ChatActionChipsView.plusIcon(color) {
            images.images[key] = image
        }
        return .string(key)
    }

    func push() {
        let tint: Value = solidTint.map { ChatInputRootGlassLoomHost.tintValue($0) } ?? .null
        let y = floor((Self.height - Self.chipHeight) / 2)
        let records: [Value] = laid.enumerated().map { index, chip in
            let isAdd = chip.chip.style == .add
            let total = (chip.emoji != nil ? Self.emojiSize + Self.emojiGap : 0) + chip.textSize.width
            let contentX = floor((chip.size.width - total) / 2)
            let label = isAdd ? L.chat.actionChipsViewNewShortcut : chip.chip.title
            return .record(LoomRecord([
                "id": .string(chip.chip.id),
                "i": .int(index),
                "w": .double(Double(chip.size.width)),
                "h": .double(Double(chip.size.height)),
                "y": .double(Double(y)),
                "lead": .double(Double(index == 0 ? Self.inset : Self.spacing)),
                "add": .bool(isAdd),
                "plus": isAdd ? plusName(chip.color) : .string(""),
                "px": .double(Double((chip.size.width - 14) / 2)),
                "py": .double(Double((chip.size.height - 14) / 2)),
                "text": .string(chip.text),
                "fg": .string(ChatInputAccessoryLoomContent.color(chip.color)),
                "tx": .double(Double(chip.emoji != nil ? contentX + Self.emojiSize + Self.emojiGap : contentX)),
                "ty": .double(Double(floor((chip.size.height - chip.textSize.height) / 2))),
                "tw": .double(Double(chip.textSize.width)),
                "emoji": .string(chip.emoji.map { "chatActionChipEmoji:\($0)" } ?? ""),
                "ex": .double(Double(contentX)),
                "ey": .double(Double(floor((chip.size.height - Self.emojiSize) / 2))),
                "es": .double(Double(Self.emojiSize)),
                "running": .bool(chip.chip.isRunning),
                "flown": .bool(flown.contains(chip.chip.id)),
                "label": .string(label),
            ]))
        }
        let value: Value = .record(LoomRecord([
            "w": .double(Double(size.width)),
            "h": .double(Double(Self.height)),
            "m": ChatInputRecordingControlsLoom.motion(transition),
            "glass": .bool(!groupedGlass),
            "tint": tint,
            "chips": .list(records),
        ]))
        guard value != last else { return }
        last = value
        CATransaction.begin()
        CATransaction.setDisableActions(!transition.isAnimated)
        _ = screen.handle("update", [value])
        CATransaction.commit()
        transition = .immediate
    }

    func anchor(for id: String) -> NSView? {
        guard let presenter = screen.presenter, let element = presenter.view.element(id: presenter.prefix + "chip.\(id)") else {
            return screen.menuAnchor
        }
        let anchor = anchors[id] ?? ChatInputDocumentMenuAnchor()
        anchors[id] = anchor
        if anchor.superview !== presenter.view {
            presenter.view.addSubview(anchor)
        }
        anchor.frame = presenter.view.rect(of: element)
        return anchor
    }

    func snapshot(id: String) -> ChatTextSendFlightSource? {
        guard let presenter = screen.presenter, presenter.view.window != nil, let element = presenter.view.element(id: presenter.prefix + "chip.\(id)"), let root = presenter.view.layer else { return nil }
        let frame = presenter.view.rect(of: element)
        guard frame.width > 0, frame.height > 0 else { return nil }
        let scale = presenter.view.window?.backingScaleFactor ?? 2
        let width = Int((frame.width * scale).rounded(.up))
        let height = Int((frame.height * scale).rounded(.up))
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: frame.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -frame.minX, y: -frame.minY)
        root.render(in: ctx)
        guard let image = ctx.makeImage() else { return nil }
        let rect = presenter.view.convert(frame, to: nil)
        let laidChip = laid.first(where: { $0.chip.id == id })
        let textX = frame.minX + (laidChip.map { chip -> CGFloat in
            let total: CGFloat = (chip.emoji != nil ? Self.emojiSize + Self.emojiGap : 0) + chip.textSize.width
            let contentX: CGFloat = floor((chip.size.width - total) / 2)
            return chip.emoji != nil ? contentX + Self.emojiSize + Self.emojiGap : contentX
        } ?? 0)
        let textBottom = frame.minY + floor((frame.height + (laidChip?.textSize.height ?? frame.height)) / 2)
        let baseline = presenter.view.convert(NSMakePoint(textX, textBottom), to: nil)
        return ChatTextSendFlightSource(contents: image, fieldRect: rect, textRect: rect, baseline: baseline)
    }
}

extension ChatControllerView {
    func setActionChipsLoom(_ chips: [ChatCustomActionChip], context: any AccountContextProtocol) -> Bool {
        guard actionChipsLoom != nil || actionChipsView == nil else { return false }
        let had = actionChipsLoom != nil
        if chips.isEmpty {
            if let current = actionChipsLoom {
                if current.screen.isAttached {
                    inputView.reserveActionChipsOverhang(duration: ChatActionChipsLoom.fadeDuration)
                }
                current.remove(animated: true)
                actionChipsLoom = nil
            }
        } else {
            let current: ChatActionChipsLoom
            let isNew = actionChipsLoom == nil
            if let existing = actionChipsLoom {
                current = existing
            } else {
                guard let created = ChatActionChipsLoom(context: context) else { return false }
                created.launch = { [weak self] source in
                    self?.launchChipFlight?(source)
                }
                inputView.actionChips = created
                actionChipsLoom = created
                current = created
            }
            if isNew {
                current.show(in: inputView, animated: true)
            }
            current.update(chips, animated: !isNew)
            layoutActionChipsLoom(transition: .immediate)
        }
        if had != (actionChipsLoom != nil) {
            inputChanged(height: inputView.height(for: frame.width), animated: true)
        }
        return had || actionChipsLoom != nil
    }

    func layoutActionChipsLoom(transition: ContainedViewLayoutTransition) {
        guard let chips = actionChipsLoom else { return }
        chips.updateLayout(field: inputView.transcriptionFrame(in: chips.view.superview ?? inputView), transition: transition)
    }
}
