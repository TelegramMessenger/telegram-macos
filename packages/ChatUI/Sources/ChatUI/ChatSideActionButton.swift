import Cocoa
import TGUIKit
import ChatModeTypes
import TelegramTheme

final class ChatSideActionButton: Control {
    static let height: CGFloat = 32
    private static let iconSize: CGFloat = 16
    private static let spacing: CGFloat = 6
    private static let padding: CGFloat = 14
    private static var font: NSFont { .medium(.text) }

    private static func segmentWidth(_ button: ChatCustomSideAction.Button) -> CGFloat {
        let text = (button.label as NSString).size(withAttributes: [.font: font]).width
        return ceil(padding * 2 + iconSize + spacing + text)
    }

    static func size(_ action: ChatCustomSideAction) -> NSSize {
        let width = action.buttons.reduce(0) { $0 + segmentWidth($1) }
        return NSMakeSize(max(height, width), height)
    }

    private final class Segment: View {
        let icon = ImageView()
        let progress = ProgressIndicator(frame: NSMakeRect(0, 0, 14, 14))
        let text = TextView()
        var button: ChatCustomSideAction.Button?

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(icon)
            addSubview(progress)
            addSubview(text)
            icon.contentGravity = .resizeAspect
            icon.isAccessibilityDecorative = true
            progress.isHidden = true
            text.userInteractionEnabled = false
            text.isSelectable = false
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            return nil
        }

        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func update(_ button: ChatCustomSideAction.Button) {
            self.button = button
            let color: NSColor
            switch button.state {
            case .ready:
                color = theme.colors.text
            case .working, .done:
                color = theme.colors.text.withAlphaComponent(0.8)
            case .unavailable:
                color = theme.colors.grayText
            }
            icon.image = ChatInputChipsView.symbol(button.symbol, color: color, size: 13, weight: .semibold)
            icon.isHidden = button.state == .working
            progress.progressColor = color
            progress.isHidden = button.state != .working
            let layout = TextViewLayout(.initialize(string: button.label, color: color, font: ChatSideActionButton.font), maximumNumberOfLines: 1)
            layout.measure(width: .greatestFiniteMagnitude)
            text.update(layout)
            setAccessibilityLabel(button.label)
            needsLayout = true
        }

        override func layout() {
            super.layout()
            let size = ChatSideActionButton.iconSize
            let total = size + ChatSideActionButton.spacing + text.frame.width
            let x = floor((frame.width - total) / 2)
            icon.frame = NSMakeRect(x, floor((frame.height - size) / 2), size, size)
            progress.setFrameOrigin(NSMakePoint(x + floor((size - progress.frame.width) / 2), floor((frame.height - progress.frame.height) / 2)))
            text.setFrameOrigin(NSMakePoint(x + size + ChatSideActionButton.spacing, floor((frame.height - text.frame.height) / 2)))
        }
    }

    private let glass = LiquidGlassView(frame: NSRect(origin: .zero, size: NSMakeSize(ChatSideActionButton.height, ChatSideActionButton.height)), cornerRadius: ChatSideActionButton.height / 2, hasShadow: true, hasBorder: true)
    private var segments: [Segment] = []
    private var dividers: [View] = []
    private var action: ChatCustomSideAction?

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        scaleOnClick = true
        interactiveGlassView = glass
        addSubview(glass)
        set(handler: { [weak self] _ in
            self?.invokeSegment()
        }, for: .Click)
        contextMenu = { [weak self] in
            guard let items = self?.action?.menu(), !items.isEmpty else {
                return nil
            }
            let menu = ContextMenu()
            for item in items {
                menu.addItem(item)
            }
            return menu
        }
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func invokeSegment() {
        guard let event = Control.currentInteractionEvent, !segments.isEmpty else {
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let segment = segments.first(where: { point.x < $0.frame.maxX }) ?? segments[segments.count - 1]
        guard let button = segment.button, button.state == .ready || (button.state == .done && button.symbol == "square.and.pencil") else {
            return
        }
        button.invoke()
    }

    func update(_ action: ChatCustomSideAction) {
        self.action = action
        while segments.count < action.buttons.count {
            let segment = Segment(frame: .zero)
            addSubview(segment)
            segments.append(segment)
        }
        while segments.count > action.buttons.count {
            segments.removeLast().removeFromSuperview()
        }
        while dividers.count < max(0, action.buttons.count - 1) {
            let divider = View()
            addSubview(divider)
            dividers.append(divider)
        }
        while dividers.count > max(0, action.buttons.count - 1) {
            dividers.removeLast().removeFromSuperview()
        }
        for (segment, button) in zip(segments, action.buttons) {
            segment.update(button)
        }
        for divider in dividers {
            divider.backgroundColor = theme.colors.border
        }
        setFrameSize(ChatSideActionButton.size(action))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        var x: CGFloat = 0
        for (index, segment) in segments.enumerated() {
            let width = segment.button.map(ChatSideActionButton.segmentWidth) ?? 0
            segment.frame = NSMakeRect(x, 0, width, frame.height)
            x += width
            if index < dividers.count {
                dividers[index].frame = NSMakeRect(floor(x), 8, 1, frame.height - 16)
            }
        }
    }
}
